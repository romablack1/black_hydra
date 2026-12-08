#!/usr/bin/env python3
"""Install the V11 lazy-EventChannel-compatible recovery patchers fail-closed."""
from __future__ import annotations

import argparse
import datetime as dt
import hashlib
import os
import shutil
import stat
from pathlib import Path

FILES = {
    "AI_HANDOFF/KWIN_NATIVE_OVERLAY/scripts/apply_kwin_runtime_recovery.py": {
        "old": "247f6f2c6b997ed678e068f2bd6df0e57428329db0bfe322750a198aab98c346",
        "new": "5d11fa6a98bc75c6b52cd0c0968196fbade40c8b99fa2f146cb993a4b57f203d",
        "payload": "apply_kwin_runtime_recovery.py",
    },
    "AI_HANDOFF/KWIN_NATIVE_OVERLAY/scripts/apply_kwin_runtime_recovery_v9.py": {
        "old": "247f6f2c6b997ed678e068f2bd6df0e57428329db0bfe322750a198aab98c346",
        "new": "5d11fa6a98bc75c6b52cd0c0968196fbade40c8b99fa2f146cb993a4b57f203d",
        "payload": "apply_kwin_runtime_recovery_v9.py",
    },
    "AI_HANDOFF/KWIN_NATIVE_OVERLAY/scripts/repair_phase3_first_frame_v9.py": {
        "old": "d5dd801c1b3387396ca8cff04af527f71bd2f8c9f39b2390136403b315a49beb",
        "new": "6c6805ecb6f4cffb21e941beadc73965dd2c45d0b93dd676f7cfcca76cd2a408",
        "payload": "repair_phase3_first_frame_v9.py",
    },
}


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--project", required=True, type=Path)
    args = parser.parse_args()
    project = args.project.expanduser().resolve()
    payload_root = project / "AI_HANDOFF/PHASE3_V11_PATCH_PAYLOAD/scripts"

    if not (project / "pubspec.yaml").is_file():
        raise RuntimeError(f"not a Flutter project: {project}")

    plan: list[tuple[Path, Path, str]] = []
    for relative, metadata in FILES.items():
        target = project / relative
        payload = payload_root / metadata["payload"]
        if not target.is_file() or not payload.is_file():
            raise RuntimeError(f"required V9/V11 patcher file missing: {target} / {payload}")
        payload_hash = sha256(payload)
        if payload_hash != metadata["new"]:
            raise RuntimeError(f"V11 payload hash mismatch: {payload}")
        current_hash = sha256(target)
        if current_hash not in (metadata["old"], metadata["new"]):
            raise RuntimeError(
                f"unknown local revision for {relative}: {current_hash}; no files changed"
            )
        if current_hash != metadata["new"]:
            plan.append((target, payload, relative))

    if not plan:
        print("PHASE3_RUNTIME_RECOVERY_V11_ALREADY_APPLIED")
        return 0

    stamp = dt.datetime.now().strftime("%Y%m%d_%H%M%S")
    backup = project / f"_phase3_runtime_recovery_v11_backup_{stamp}"
    backup.mkdir(parents=True, exist_ok=False)
    changed: list[tuple[Path, Path]] = []
    try:
        for target, payload, relative in plan:
            backup_path = backup / relative
            backup_path.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(target, backup_path)
            changed.append((target, backup_path))
            mode = stat.S_IMODE(target.stat().st_mode)
            temporary = target.with_name(target.name + ".v11tmp")
            try:
                shutil.copyfile(payload, temporary)
                os.chmod(temporary, mode)
                os.replace(temporary, target)
            finally:
                if temporary.exists():
                    temporary.unlink()
            expected = FILES[relative]["new"]
            actual = sha256(target)
            if actual != expected:
                raise RuntimeError(f"post-write SHA-256 mismatch for {relative}: {actual}")
    except Exception:
        for target, backup_path in reversed(changed):
            shutil.copy2(backup_path, target)
        raise

    print(f"PHASE3_RUNTIME_RECOVERY_V11_PATCHED backup={backup}")
    for target, _, relative in plan:
        print(f"UPDATED {relative} sha256={sha256(target)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
