#!/usr/bin/env bash
set -Eeuo pipefail
PROJECT="${1:-$HOME/black_hydra_kwin_dev_20261207_212426/BLACK_HYDRA_HANDOFF/PROJECT_SOURCE}"
PROJECT="$(realpath "$PROJECT")"
P1="$PROJECT/AI_HANDOFF/KWIN_NATIVE_OVERLAY"
P2="$PROJECT/AI_HANDOFF/KWIN_EIS_OVERLAY"
[[ -f "$PROJECT/pubspec.yaml" ]] || { echo "PROJECT_SOURCE not found: $PROJECT" >&2; exit 2; }
python3 "$P2/patcher/rollback_part2.py" --project "$PROJECT"
python3 "$P1/scripts/rollback_kwin_native_overlay.py" --project "$PROJECT"
echo "BLACK_HYDRA_PART1_PART2_ROLLBACK_OK"
echo "Local flutter_webrtc dependency override was intentionally retained."
echo "Installed ~/.local/opt/black-hydra/black_hydra was not changed."
