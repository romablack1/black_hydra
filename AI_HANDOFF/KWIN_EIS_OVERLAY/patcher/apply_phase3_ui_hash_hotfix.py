#!/usr/bin/env python3
"""Allow the exact +39 handoff UI source hash after structural anchor review.

This modifies only apply_phase3_normalized_input.py's strict UI hash allow-list.
It does not modify Dart sources or relax the patcher's structural anchors.
"""
from __future__ import annotations

import argparse
import hashlib
import shutil
from datetime import datetime
from pathlib import Path

KNOWN_HANDOFF_UI_SHA256 = (
    "66b81ebc5ec13304163445b6d5d5068f729838131c88dbb6f10997ae9842ace6"
)
OLD_UI_SET = '''KNOWN_UI_BASE_SHA256 = {
    "36829ddc61c54a92ae223e5de65caf856055ccf1ee251482653c58971d42e8f7",
    "ae23ed14fd83f45b9d920d9c0475a747fe2a1271f6923e0b806cf61a981d85d4",
}'''
NEW_UI_SET = '''KNOWN_UI_BASE_SHA256 = {
    "36829ddc61c54a92ae223e5de65caf856055ccf1ee251482653c58971d42e8f7",
    "ae23ed14fd83f45b9d920d9c0475a747fe2a1271f6923e0b806cf61a981d85d4",
    "66b81ebc5ec13304163445b6d5d5068f729838131c88dbb6f10997ae9842ace6",
}'''
EXPECTED_SERVICE_ANCHOR = 'EXPECTED_SERVICE = "f5a62f2fd25a57742057b72e9109c5ddb96d00519d5eae3bb07c1f33a6cfa4dd"'
EXPECTED_CPP_ANCHOR = 'KNOWN_PHASE2_LIBEI_EIS_CPP_SHA256 = "2273999ca3661762703474768cd65fb448cf04ce099a595214064b91e29ead5d"'


def digest(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--project", required=True, type=Path)
    args = parser.parse_args()
    project = args.project.expanduser().resolve()
    patcher = project / "AI_HANDOFF/KWIN_EIS_OVERLAY/patcher/apply_phase3_normalized_input.py"
    if not patcher.is_file():
        raise SystemExit(f"ERROR: Phase-3 normalized-input patcher not found: {patcher}")

    original = patcher.read_text(encoding="utf-8")
    if NEW_UI_SET in original:
        print("PHASE3_HANDOFF_UI_HASH_HOTFIX_ALREADY_APPLIED")
        return 0
    if original.count(OLD_UI_SET) != 1:
        raise SystemExit(
            "ERROR: Unexpected Phase-3 patcher UI allow-list revision; "
            "expected the two known +39 hashes exactly once. No files changed."
        )
    if original.count(EXPECTED_SERVICE_ANCHOR) != 1 or original.count(EXPECTED_CPP_ANCHOR) != 1:
        raise SystemExit(
            "ERROR: Phase-3 service/native anchors do not match the reviewed V3 patcher. "
            "No files changed."
        )

    updated = original.replace(OLD_UI_SET, NEW_UI_SET, 1)
    if updated.count(NEW_UI_SET) != 1 or updated.count(OLD_UI_SET):
        raise SystemExit("ERROR: UI allow-list postcondition failed. No files changed.")
    if updated.count(KNOWN_HANDOFF_UI_SHA256) != 1:
        raise SystemExit("ERROR: new UI hash must occur exactly once. No files changed.")
    if updated.count(EXPECTED_SERVICE_ANCHOR) != 1 or updated.count(EXPECTED_CPP_ANCHOR) != 1:
        raise SystemExit("ERROR: unrelated Phase-3 patcher anchors changed. No files changed.")

    stamp = datetime.now().strftime("%Y%m%d_%H%M%S")
    backup_root = project / f"_phase3_ui_hash_hotfix_backup_{stamp}"
    backup = backup_root / patcher.relative_to(project)
    backup.parent.mkdir(parents=True, exist_ok=False)
    shutil.copy2(patcher, backup)
    temporary = patcher.with_name(patcher.name + ".v5.tmp")
    try:
        temporary.write_text(updated, encoding="utf-8")
        temporary.replace(patcher)
    except Exception:
        if backup.exists():
            shutil.copy2(backup, patcher)
        raise

    print("PHASE3_HANDOFF_UI_HASH_HOTFIX_APPLIED")
    print(f"KNOWN_HANDOFF_UI_SHA256={KNOWN_HANDOFF_UI_SHA256}")
    print(f"BACKUP={backup}")
    print(f"PATCHER_SHA256={digest(patcher.read_bytes())}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
