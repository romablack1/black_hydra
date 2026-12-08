#!/usr/bin/env bash
# Run Phase 3 integration and Phase 4 full regression as one checkpointed job.
# Each phase keeps its own timestamped log/report; stop on first failure.
set -Eeuo pipefail
PROJECT="${1:-$HOME/black_hydra_kwin_dev_20261207_212426/BLACK_HYDRA_HANDOFF/PROJECT_SOURCE}"
PROJECT="$(realpath "$PROJECT")"
HERE="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

[[ -f "$PROJECT/pubspec.yaml" ]] || { echo "PROJECT_SOURCE/pubspec.yaml not found: $PROJECT" >&2; exit 2; }
[[ -x "$HERE/run_phase_3.sh" ]] || { echo "run_phase_3.sh not executable" >&2; exit 2; }
[[ -x "$HERE/run_phase_4.sh" ]] || { echo "run_phase_4.sh not executable" >&2; exit 2; }

echo "============================================================"
echo "BLACK HYDRA 1.2.4+39 — COMPLETE BUILD/TEST VALIDATION"
echo "Project: $PROJECT"
echo "The installed application is not replaced by these phases."
echo "============================================================"

echo
echo "========== PHASE 3: KWIN RECOVERY + EIS + DEBUG/RELEASE =========="
bash "$HERE/run_phase_3.sh" "$PROJECT"

echo
echo "========== PHASE 4: FULL ANALYZE + FULL TEST SUITE =========="
bash "$HERE/run_phase_4.sh" "$PROJECT"

echo
echo "ALL_AUTOMATED_PHASES_3_AND_4_OK"
echo "This is build/test validation only. The live Plasma/phone checklist remains mandatory."
