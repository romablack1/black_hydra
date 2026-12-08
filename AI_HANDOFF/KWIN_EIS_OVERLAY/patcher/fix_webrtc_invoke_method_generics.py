#!/usr/bin/env python3
"""Repair the four WebRTC.invokeMethod calls for flutter_webrtc 1.7.0.

The 1.7.0 API is invokeMethod<T, P>(methodName, [param]); both generic
arguments must be supplied explicitly. This patcher is idempotent, creates
backups, and refuses unknown source variants rather than doing broad edits.
"""
from __future__ import annotations

import argparse
import hashlib
import re
import shutil
from datetime import datetime
from pathlib import Path

REPLACEMENTS = (
    (
        "WebRTC.invokeMethod<Map<dynamic, dynamic>>(",
        "WebRTC.invokeMethod<Map<dynamic, dynamic>, Map<String, Object?>>(",
        "start result + argument map",
    ),
    (
        "WebRTC.invokeMethod<bool>(_activeMethod)",
        "WebRTC.invokeMethod<bool, dynamic>(_activeMethod)",
        "active result + no argument",
    ),
    (
        "WebRTC.invokeMethod<bool>(_stopMethod)",
        "WebRTC.invokeMethod<bool, dynamic>(_stopMethod)",
        "stop result + no argument",
    ),
    (
        "WebRTC.invokeMethod<bool>(_sendMethod, <String, Object?>{",
        "WebRTC.invokeMethod<bool, Map<String, Object?>>(_sendMethod, <String, Object?>{",
        "send result + argument map",
    ),
)

RELATIVE_TARGETS = (
    Path("lib/services/kde_remote_desktop_input.dart"),
    Path("AI_HANDOFF/KWIN_EIS_OVERLAY/native/kde_remote_desktop_input.dart"),
    Path("AI_HANDOFF/KWIN_EIS_OVERLAY/application/lib/services/kde_remote_desktop_input.dart"),
)


def digest(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def transform(path: Path) -> tuple[bytes, bool]:
    original = path.read_text(encoding="utf-8")
    updated = original
    changed = False
    for old, new, label in REPLACEMENTS:
        count = updated.count(old)
        if count == 1:
            updated = updated.replace(old, new, 1)
            changed = True
        elif count == 0 and new in updated:
            # This call site is already fixed. Continue idempotently.
            continue
        else:
            raise RuntimeError(
                f"{path}: expected exactly one original or fixed anchor for {label}; "
                f"original_count={count}, fixed_present={new in updated}"
            )
    # The four bridge calls are the only invokeMethod calls in this service.
    old_calls = [old for old, _new, _label in REPLACEMENTS if old in updated]
    if old_calls:
        raise RuntimeError(f"{path}: old invokeMethod signature(s) remain: {old_calls}")
    return updated.encode("utf-8"), changed


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project", required=True, type=Path)
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args()
    project = args.project.expanduser().resolve()
    service = project / RELATIVE_TARGETS[0]
    existing_targets = [project / rel for rel in RELATIVE_TARGETS if (project / rel).is_file()]
    if not service.is_file() and not any(p.is_file() for p in existing_targets[1:]):
        parser.error(f"Не найден сервис и overlay-файлы для исправления: {service}")

    plugin_utils = project / "third_party/flutter_webrtc_local/lib/src/native/utils.dart"
    if plugin_utils.is_file():
        signature = plugin_utils.read_text(encoding="utf-8")
        if not re.search(r"Future\s*<\s*T\s*\?>\s+invokeMethod\s*<\s*T\s*,\s*P\s*>", signature):
            raise RuntimeError(
                "Локальный flutter_webrtc не совпадает с ожидаемым API invokeMethod<T, P>; "
                "файлы проекта не изменены."
            )

    changed: list[tuple[Path, bytes, bytes]] = []
    for rel in RELATIVE_TARGETS:
        path = project / rel
        if not path.is_file():
            # Fresh source trees do not have the service until Part 2 is applied.
            continue
        new_bytes, did_change = transform(path)
        if did_change:
            changed.append((path, path.read_bytes(), new_bytes))

    if not changed:
        if not service.is_file():
            raise RuntimeError(f"No patchable service found: {service}")
        print("WEBRTC_INVOKE_METHOD_GENERICS_ALREADY_FIXED")
        return 0
    for path, _old, _new in changed:
        print(f"WOULD_PATCH {path.relative_to(project)}" if args.dry_run else f"PATCH {path.relative_to(project)}")
    if args.dry_run:
        print(f"DRY_RUN_OK files={len(changed)}")
        return 0

    stamp = datetime.now().strftime("%Y%m%d_%H%M%S")
    backup_root = project / "AI_HANDOFF/KWIN_EIS_OVERLAY_BACKUP"
    backup_dir = backup_root / f"invoke_method_generics_{stamp}"
    backup_dir.mkdir(parents=True, exist_ok=False)
    manifest = []
    for path, old_bytes, _new_bytes in changed:
        rel = path.relative_to(project)
        backup = backup_dir / rel
        backup.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(path, backup)
        manifest.append({"path": str(rel), "sha256_before": hashlib.sha256(old_bytes).hexdigest()})
    (backup_dir / "manifest.txt").write_text(
        "BLACK HYDRA invokeMethod generic repair backup\n" +
        "\n".join(f"{item['sha256_before']}  {item['path']}" for item in manifest) + "\n",
        encoding="utf-8",
    )
    try:
        for path, _old, new_bytes in changed:
            temp = path.with_name(path.name + ".invoke_method_fix.tmp")
            temp.write_bytes(new_bytes)
            temp.replace(path)
    except Exception:
        for path, old_bytes, _new_bytes in changed:
            temp = path.with_name(path.name + ".invoke_method_rollback.tmp")
            temp.write_bytes(old_bytes)
            temp.replace(path)
        raise
    print(f"BACKUP={backup_dir}")
    print(f"WEBRTC_INVOKE_METHOD_GENERICS_FIXED files={len(changed)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
