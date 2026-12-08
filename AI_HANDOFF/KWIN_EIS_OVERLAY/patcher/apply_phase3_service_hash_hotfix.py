#!/usr/bin/env python3
"""Allow the exact Phase-2 service fixture hash found in the V3 regression run.

This changes only the Phase-3 source patcher's allow-list. It does NOT modify
lib/services/kde_remote_desktop_input.dart or any production application code.
The Phase-3 patcher still replaces only byte-for-byte known source variants.
"""
from __future__ import annotations

import argparse
import hashlib
import shutil
from datetime import datetime
from pathlib import Path

KNOWN_PHASE2_REMOTE_INPUT_SERVICE_SHA256 = (
    "4ffb957f432b7a7c166b870c14799d1bcd1c5d884bf00a4e889f350fee9aea99"
)
EXPECTED_SERVICE_SHA256 = "f5a62f2fd25a57742057b72e9109c5ddb96d00519d5eae3bb07c1f33a6cfa4dd"

OLD_ALLOWED_LINE = (
    '            if path.name == "kde_remote_desktop_eis.cc" else {EXPECTED_SERVICE}'
)
NEW_ALLOWED_LINE = (
    '            if path.name == "kde_remote_desktop_eis.cc" else '
    '{EXPECTED_SERVICE, KNOWN_PHASE2_REMOTE_INPUT_SERVICE_SHA256}'
)


def digest(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--project", required=True, type=Path)
    args = parser.parse_args()
    project = args.project.expanduser().resolve()
    patcher = (
        project / "AI_HANDOFF/KWIN_EIS_OVERLAY/patcher/"
        "apply_phase3_normalized_input.py"
    )
    if not patcher.is_file():
        raise SystemExit(f"ERROR: Phase-3 patcher not found: {patcher}")

    text = patcher.read_text(encoding="utf-8")
    const_line = (
        'KNOWN_PHASE2_REMOTE_INPUT_SERVICE_SHA256 = '
        f'"{KNOWN_PHASE2_REMOTE_INPUT_SERVICE_SHA256}"'
    )
    if const_line in text and NEW_ALLOWED_LINE in text:
        print("PHASE3_REMOTE_INPUT_SERVICE_HASH_HOTFIX_ALREADY_APPLIED")
        return 0

    expected_marker = (
        f'EXPECTED_SERVICE = "{EXPECTED_SERVICE_SHA256}"\n'
    )
    if text.count(expected_marker) != 1:
        raise SystemExit(
            "ERROR: Unexpected Phase-3 patcher revision: EXPECTED_SERVICE anchor "
            "does not match exactly once. No files changed."
        )
    if text.count(OLD_ALLOWED_LINE) != 1:
        raise SystemExit(
            "ERROR: Unexpected Phase-3 allowed-hash block: expected exact service "
            "allow-list anchor once. No files changed."
        )

    # Insert exact known hash after EXPECTED_SERVICE and expand only the
    # service-file allow-list. Native C++ allow-list remains unchanged.
    updated = text.replace(
        expected_marker,
        expected_marker + const_line + "\n",
        1,
    )
    if updated.count(NEW_ALLOWED_LINE):
        raise SystemExit("ERROR: New allow-list already present without constant.")
    updated = updated.replace(OLD_ALLOWED_LINE, NEW_ALLOWED_LINE, 1)

    # Confirm the patcher still has the same fixed target service and the
    # known intermediate is added only as an alternative accepted input.
    if f'EXPECTED_SERVICE = "{EXPECTED_SERVICE_SHA256}"' not in updated:
        raise SystemExit("ERROR: Original expected service digest was altered.")
    if updated.count(const_line) != 1 or updated.count(NEW_ALLOWED_LINE) != 1:
        raise SystemExit("ERROR: Hotfix postcondition failed; no files changed.")
    if "else {EXPECTED_SERVICE, KNOWN_PHASE2_REMOTE_INPUT_SERVICE_SHA256}" not in updated:
        raise SystemExit("ERROR: Service allow-list postcondition failed.")

    stamp = datetime.now().strftime("%Y%m%d_%H%M%S")
    backup_root = project / f"_phase3_service_hash_hotfix_backup_{stamp}"
    backup = backup_root / patcher.relative_to(project)
    backup.parent.mkdir(parents=True, exist_ok=False)
    shutil.copy2(patcher, backup)
    tmp = patcher.with_name(patcher.name + ".v4.tmp")
    try:
        tmp.write_text(updated, encoding="utf-8")
        tmp.replace(patcher)
    except Exception:
        if backup.exists():
            shutil.copy2(backup, patcher)
        raise

    print("PHASE3_REMOTE_INPUT_SERVICE_HASH_HOTFIX_APPLIED")
    print(f"KNOWN_PHASE2_SERVICE_SHA256={KNOWN_PHASE2_REMOTE_INPUT_SERVICE_SHA256}")
    print(f"EXPECTED_SERVICE_SHA256_RETAINED={EXPECTED_SERVICE_SHA256}")
    print(f"BACKUP={backup}")
    print(f"PATCHER_SHA256={digest(patcher.read_bytes())}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
