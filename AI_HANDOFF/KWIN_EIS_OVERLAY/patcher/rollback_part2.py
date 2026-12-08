#!/usr/bin/env python3
"""Rollback the most recent Part 2 overlay without removing the local plugin override."""
from __future__ import annotations
import argparse
import json
import shutil
from pathlib import Path


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--project", required=True, type=Path)
    args = parser.parse_args()
    project = args.project.expanduser().resolve()
    root = project / "AI_HANDOFF/KWIN_EIS_OVERLAY_BACKUP"
    backups = sorted(root.glob("part2_*")) if root.exists() else []
    if not backups:
        raise SystemExit("No Part 2 backup was found.")
    backup = backups[-1]
    manifest = json.loads((backup / "manifest.json").read_text())
    for entry in reversed(manifest):
        dest = project / entry["path"]
        old = backup / entry["path"]
        if entry["existed"]:
            if not old.is_file():
                raise SystemExit(f"Backup file missing: {old}")
            dest.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(old, dest)
        elif dest.exists():
            if dest.is_dir():
                shutil.rmtree(dest)
            else:
                dest.unlink()
    print("BLACK_HYDRA_PART2_ROLLED_BACK")
    print(f"Restored from: {backup}")
    print("The local flutter_webrtc dependency override and the installed app were not changed.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
