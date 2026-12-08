#!/usr/bin/env bash
# Apply the narrow V4 Phase-3 fixture hash correction, then run the existing
# one-shot Phase 3 + Phase 4 validation. Does not install/replace the app.
set -Eeuo pipefail
PROJECT="${1:-$HOME/black_hydra_kwin_dev_20261207_212426/BLACK_HYDRA_HANDOFF/PROJECT_SOURCE}"
PROJECT="$(realpath "$PROJECT")"
HERE="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
AI_HANDOFF="$(cd -- "$HERE/.." && pwd)"

[[ -f "$PROJECT/pubspec.yaml" ]] || { echo "ERROR: no pubspec.yaml in $PROJECT" >&2; exit 2; }
[[ -f "$AI_HANDOFF/KWIN_EIS_OVERLAY/patcher/apply_phase3_normalized_input.py" ]] || {
  echo "ERROR: V3 Phase-3 patcher is missing under $AI_HANDOFF" >&2; exit 2;
}
[[ -f "$PROJECT/AI_HANDOFF/scripts/run_all_validation.sh" ]] || {
  echo "ERROR: run_all_validation.sh is missing under $PROJECT/AI_HANDOFF/scripts" >&2; exit 2;
}

echo "=== Test Phase-3 service fixture hash correction ==="
python3 "$AI_HANDOFF/KWIN_EIS_OVERLAY/tests/test_phase3_service_hash_hotfix.py"

echo
echo "=== Apply Phase-3 known service fixture hash correction ==="
python3 "$AI_HANDOFF/KWIN_EIS_OVERLAY/patcher/apply_phase3_service_hash_hotfix.py" --project "$PROJECT"

echo
echo "=== Phase 3 + Phase 4 ==="
bash "$PROJECT/AI_HANDOFF/scripts/run_all_validation.sh" "$PROJECT"
